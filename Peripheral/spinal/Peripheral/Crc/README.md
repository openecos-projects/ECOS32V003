# ECOS32V003 CRC-32 校验模块

基址 `0x4000C000`，窗口 4 KiB。供 CPU 对 Flash、SRAM 或串口接收的字节流做增量校验。当前使用 ECOS 自定义寄存器，保持 DMA 访问白名单不变。串行接收由 DMA 写 SRAM，CPU 在缓冲区交接后按有效长度计算 CRC。SPI 帧级 CRC-16 和 I2C PEC 已在各自接口内实现，本轮不重复添加到通用模块。无中断，无独立 RCC 门控位，系统复位恢复默认模式和初值。CRC 用来检测意外数据损坏，不能证明固件来源。

## 模式

| CTRL | 算法 | 多项式 | 初值 | 输入和输出反射 | 最终异或值 | ASCII `123456789` |
|---|---|---|---|---|---|---|
| 0 | CRC-32/ISO-HDLC，默认，与 Python `zlib.crc32` 一致 | `04C11DB7` | `FFFFFFFF` | 是 | `FFFFFFFF` | `CBF43926` |
| 1 | CRC-32/MPEG-2 | `04C11DB7` | `FFFFFFFF` | 否 | `00000000` | `0376E6E7` |

两种模式均按字节地址递增处理，模式 1 也不会交换字内字节顺序。对接已有校验程序时请核对字节序、反射与尾部填充约定。

## 寄存器和总线

| 偏移 | 名称 | 读 | 写 |
|---|---|---|---|
| `00` | DR | 当前已执行最终异或的结果，读取不改变状态 | 追加 WSTRB 选中的字节，从 lane 0 到 lane 3 |
| `04` | CTRL | 当前模式 | 整字写 0 或 1，选择模式并从头开始，即使模式未变也会重新初始化 |

- 读写地址必须指向寄存器首字节。DR 支持 `sb`、`sh`、`sw`。例如写 `0x34333231` 后再写 `0x38373635`，最后 `sb 0x39`，输入恰好为九个字节。用 `sw` 写最后一个字节会多算三个字节。
- DR 允许稀疏掩码。`WSTRB=0101` 只追加 lane 0 和 lane 2。两个合法寄存器的零掩码写均无操作。其余 CTRL 部分写、非法模式、非对齐及未实现地址返回 SLVERR，非法读返回零。
- AXI4-Lite 每方向一笔在途，AW 和 W 可任意先后。收齐两者后逐拍处理到最高有效 lane，最多 4 拍，BVALID 表示写已完成。处理期间阻塞新读，避免读到中间值。和最后一个输入握手同拍接受的 AR 返回旧结果。R、B 等待期间响应稳定。并发软件必须自行串行化整个校验会话。

## 固件示例

下面按单字节追加，不要求输入指针对齐。要分块校验，在第一块前初始化一次，后续块继续写 DR，最后才读结果。实际 RV32 混合字宽访问示例见 [crc.S](test/crc.S)。

```c
#include <stdint.h>
#include <stddef.h>

uint32_t crc32_image(const uint8_t *p, size_t len) {
    volatile uint32_t *const crc = (volatile uint32_t *)0x4000C000u;
    crc[1] = 0;
    for (size_t i = 0; i < len; ++i)
        *(volatile uint8_t *)crc = p[i];
    return crc[0];
}
```

## 验证

从仓库根目录执行 `Peripheral/spinal/Peripheral/Crc/test/check.sh`。需要 SpinalHDL 工程工具、Python 3、Icarus 和 Yosys。设置 `LIBERTY` 为 ICS55 SVT 慢角库绝对路径可追加映射和零延迟门级测试。软件参考值由 [vectors.py](test/vectors.py) 固定随机种子生成，ISO-HDLC 使用 zlib，MPEG-2 使用逐位模型。每档 2,048 组增量写入，覆盖 16 种掩码、分离握手、背压、读快照、非法写入、复位打断及两个标准检查值。

`Peripheral/spinal/Soc/test/check-atim.sh` 在两个 SoC 顶层用无缓存 Darch CPU 从 Flash 读取测试串，混用字、半字、字节写入及分段读取。MPC 启动程序另验证 WWDG 重启清除非空 CRC 状态。独立功能仿真不能代替整机时序和物理签核。
