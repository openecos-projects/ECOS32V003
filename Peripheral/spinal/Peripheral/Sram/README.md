# 20 KiB SRAM 验收

| Bank | CPU、DMA 地址范围 | ICS55 宏 | 字数 |
|---|---|---|---:|
| 0 | `10000000`～`10001FFF` | `ics55_ecos_sram_2048x32_m8` | 2,048 |
| 1 | `10002000`～`10004FFF` | `ics55_ecos_sram_3072x32_m8` | 3,072 |

每个 Bank 使用独立的单端口同步宏。地址先判断范围，再减去 Bank 基址转换为本地字索引。命令、宏同步访问、读回寄存共三拍。最多保存三个读响应，读阻塞时允许继续写。读写同时可用时按上一次授权轮换，复位后第一次冲突读优先。WSTRB 按字节展开为低有效 WEB。已执行的写不能靠复位撤销，复位清除在途控制和应答，不清空 SRAM。上电时内容未知，启动代码须初始化所用区域。

从仓库根目录执行以下命令。需要本地 ICS55 同步宏模型和 Icarus，详见 [SoC 测试](../../Soc/test/README.md)。

```bash
Peripheral/spinal/Soc/test/check-atim.sh
Peripheral/spinal/Peripheral/Sram/test/check.sh
Peripheral/spinal/Soc/test/map-fabric.sh
```

[独立测试](test/sram_tb.sv) 直接实例化 50、80、100 MHz SoC 生成文件中的 `AxiSram` 和 `AxiSram_1`，接厂商模型。逐字写入地址相关数据，倒序读回；在两端和中间页边界覆盖全部 16 个字节掩码、字节写、半字写、同址读写两种授权次序、R/B 阻塞复位。向首地址之前和尾地址之后访问时要求 DECERR 且不改变内部数据。读队列用正常、越界、正常三拍填满，检查背压写入后旧快照和后续新值。

每档 8 KiB Bank 6,435 项、12 KiB Bank 9,507 项读响应断言通过，另检查写应答、握手及复位。整机双主机回归还覆盖全地址、字节掩码、不同 Bank 并发和突发。这里只验证 RTL 协议与模型行为，没有覆盖掉电保持、制造缺陷、版图寄生或存储器生产测试。
