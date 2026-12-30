# SRAM 二级 SPI NOR 烧录程序

`boot/flash.py` 先使用原有 [ROM 下载协议](../README.md) 将 `loader.bin` 放入 SRAM，再切换 UART 波特率并从物理 Flash 偏移 0 起写入标准 RV32 小端镜像。Boot ROM 和 RTL 都无需更改。烧录程序链接到 `0x10000000`，使用 DMA0、硬件 CRC、CLINT 和[自研 Flash 控制器](../../Peripheral/spinal/Peripheral/Flash/README.md)。

**擦除范围**为 `[0, ceil(文件长度/4096) × 4096)`。最后一个扇区超出文件的部分会变成 `0xFF`。请先备份原有数据。没有断电保护、双镜像回滚、签名认证或自动续传。只在可信实验环境中接入物理串口，不能将 CRC 视作来源验证。

## 使用

1. 在仓库根目录运行 `boot/flash/build.sh`。需要支持 RV32IM 的 GNU binutils，可用 `RISCV_PREFIX` 改前缀。生成物位于 `Peripheral/spinal/target/loader/`。应用二进制应链接到 `0x20000000`，不要传 ELF 或按字交换过的镜像。
2. 准备 Python 3、pyserial 及支持目标速率的适配器。按 [BOOT0 接线](../README.md) 连接设备，BOOT0 拉高后复位，等待 ROM 就绪。先用低速档验证实际板卡和电平。确认目标为可擦除的实验器件后运行以下命令。

```bash
python3 boot/flash.py /dev/ttyUSB0 app.bin --mbps 1 --erase
```

3. `--mbps` 支持 1、5、10。省略时，100 MHz 构建选择 10 Mbaud，其他已测的 50 MHz 构建选择 5 Mbaud。当前按 RCC 编译频率计算整数分频，槽频率须匹配。主机不自动探测 USB 转串口的上限。若切换失败，将 BOOT0 保持高并重新复位，显式选择较低速率重试。
4. 等待 `Verified CRC32`，再拉低 BOOT0 并复位。上传进度到 100% 只表示完整传输，仍需等待回读。任何失败都可能留下部分擦写的数据。不要在 NOR 正忙时强制切换到 XIP。若中途断电，待器件按数据手册恢复后从 ROM 重新下载。

当前仅接受 JEDEC `EF 40 18`，使用 24 位地址、4 KiB 扇区、256 字节页。启动时发送全 1 退出帧，读取 ID、SR1、SR2，拒绝 WIP、BP、TB、SEC 或 CMP 置位的器件，不主动修改保护配置。ID 匹配不能替代实际料号确认。其他保护机制或编程失败可能直到最终回读才被发现。

## 协议 v1

控制符以十六进制表示，多字节整数小端。所有 CRC 都是 CRC-32/ISO-HDLC，和 Python `zlib.crc32()` 一致。

| 步骤 | 设备 | 主机 |
|---|---|---|
| 一级 | 115200 8N1，原 ROM | 下载 968 字节二级镜像，等 ROM ACK |
| 协商 | 发 `46` 和最高档 `05` 或 `0A` | 发档位 `01`、`05` 或 `0A` |
| 切换 | 旧速率发 `53`，发完再切换 | 收到 `53` 后等待 10 ms，切速并发 `55` |
| 清单 | 设备检查通过才发 `48` | 发 ASCII `FLS1`、长度、整镜像 CRC、前 12 字节 CRC，共 16 字节 |
| 数据 | 每个 `47` 允许发一个新页。`52` 要求重发上一页 | 发 4 字节绝对偏移、256 字节数据、前 260 字节 CRC。最后一页以 `FF` 填充，实际只编程有效字节 |
| 校验 | 每开始回读一个扇区发 `56`。全部通过后发 `06` | 等待全部进度和最终 ACK |

接收缓存位于 `0x10002000` 和 `0x10002200`，每处占用 264 字节。DMA 接收下一页，CPU 同时操作上一页的 Flash。授权下一页仅表示上一帧 CRC 和顺序检查通过。每个扇区首包校验通过后才擦除该扇区，擦写期间不允许无限制继续发帧。每页最多重传三次。数据收完后按偏移用 `03` 从物理 Flash 逐字读取，尾部只计算有效字节。最终 CRC 不含填充。主机等待每个控制字节的上限为 4 秒，二级程序协商超时为 5 秒，等待 DMA 完成为 3 秒。UART 标称线速不等于含握手、擦写和校验的吞吐量。

| 错误码 | 含义 |
|---|---|
| `E1` | 协商、清单、长度或偏移错误 |
| `E2` | 非 ISP 模式、设备不匹配、忙或保护状态不允许 |
| `E3` | 串口错误、DMA 错误或超时 |
| `E4` | Flash 控制器报告失败 |
| `E5` | 整镜像回读 CRC 不一致 |

## 验证

```bash
boot/flash/build.sh
python3 -B boot/flash/host_test.py
python3 -B boot/flash/serial_test.py
# 准备当前分支的 MPC RTL 和模型后运行引脚仿真
mpc/prepare.sh
mpc/check.sh
NEGATIVE=1 boot/flash/check.sh
```

`host_test.py` 用模拟端点检查 4 字节至 16 MiB 的分块、偏移、尾页、重试和失败路径。`serial_test.py` 在 Linux PTY 上调用实际 CLI，覆盖两档速率和重传。`loader_tb.sv` 在 MacroTop 上以 115200 逐位传输真实二级程序，再用协商速率发送测试镜像，检查 DMA 写地址、并发、拒绝坏包、NOR 内容和复位启动。NOR 对端为 32 KiB 数字模型，模拟少量 WIP 轮询，无实际 USB 延迟或板级电气模型。`NEGATIVE=1` 追加设备 ID、保护、清单 CRC 和回读损坏测试。没有在物理 Flash 上执行烧录。
