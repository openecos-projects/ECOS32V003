# ECOS32V003 Boot ROM 与 UART SRAM 下载

首版使用 `ics55_ecos_rom_1024x32_m8_b1`，1024 × 32 位同步单端口。CPU 复位向量保持 `0x20000000`。`Soc.boot0` 经两级同步，在 RCC 系统复位保护期内采样，在 CPU 开始取指前锁存。上电、软件重启和看门狗复位都会重新采样。复位前设好绑带，保持到首条指令执行后；运行时改变电平不会立即切换映射。BOOT0 不得悬空。

| BOOT0 | CPU `0x20000000`～`0x20000FFF` | 启动用途 |
|---|---|---|
| 0 | 外部 Flash | 默认 XIP |
| 1 | 片内 Boot ROM 别名 | 串口下载至 SRAM 后执行 |

CPU 在两种模式都可通过 `0x1FFF0000`～`0x1FFF0FFF` 读取 ROM。BOOT0=1 时 Flash 接口等待显式编程命令，不会自动初始化或修改 Flash。DMA 不使用启动别名，此模式下发往 XIP 的访问返回 SLVERR。CPU 私有 ROM 接口接受单拍读，错误突发按 ARLEN 返回 SLVERR，写入排空至 WLAST 后返回 SLVERR。地址按 32 位字选择，窄读由 CPU 选取字节。ROM 仍只接收 SRAM 镜像。下载的程序可通过[自研 Flash 控制口](../Peripheral/spinal/Peripheral/Flash/README.md)访问 NOR，校验完成后拉低 BOOT0 再复位。`upload.py` 本身不擦写 Flash。需要将链接到 `0x20000000` 的用户镜像写入外部 NOR 时，使用[高速二级烧录工具](flash/README.md)。该工具保留 115200 的 ROM 恢复入口，并在 SRAM 中切换至 1、5 或 10 Mbaud。

## 接线与下载

| 功能 | 逻辑 IO | MPC `user_io` | 连接 |
|---|---:|---:|---|
| UART TX | 0 | 7 | 接主机 RX |
| UART RX | 1 | 8 | 接主机 TX，空闲高 |
| BOOT0 | 30 | 37 | 默认低，下载时高 |

这是 `mpc109-v1` 的接线草案。使用与实际 IO 电压匹配的串口并共地，不接管理核 UART。`115200 8N1`，无硬件流控。ROM 读取 `RCC+0x30` 的生成频率，用 `round(Hz/115200)-1` 设置分频。50、80、100 MHz 的分频寄存器分别为 433、693、867。实际槽频率必须与 RTL 一致。

1. 将 RV32IM 程序链接至 `0x10000000`，首字为入口指令。用 `objcopy -O binary` 生成平坦镜像。镜像长度 4～20480 字节，可以不对齐。应用自行分配栈和 BSS，避免覆盖程序。
2. 置 BOOT0 高并复位，等待启动。安装 `pyserial` 后运行 `python3 boot/upload.py /dev/ttyUSB0 app.bin`。若在复位前打开了串口监视器，发送前先关闭它。
3. 收到 ACK 后 ROM 等待 UART 发完，再以 `sp=0x10005000`、`a0=镜像字节数` 跳到 `0x10000000`。应用须自行初始化其余寄存器、异常入口及外设。ACK 只证明 ROM 校验通过，实际执行由应用自己的签名确认。

## 二进制协议

- 复位或拒绝后 ROM 发 `52`（ASCII R，以下控制字节均为十六进制），等待 ASCII `ECOS`、小端 32 位长度、小端 32 位 CRC。CRC 仅覆盖负载，使用 `zlib.crc32` 对应的 CRC-32/ISO-HDLC。
- ROM 接受完整头后发 `47`（G），主机再发送恰好指定长度的字节。ROM 不用 SRAM 栈，逐字节写入，随后从 SRAM 读回并用硬件 CRC 校验，不填充尾部。
- 成功发 `06`。格式、长度、串口错误、校验失败或帧内等待超时发 `15` 后重新就绪。等待首个 `E` 无超时；其余字节间超时约 250 ms，使用 CLINT 微秒计数低字做模减。可运行 `DROPOUT=1 boot/test/check.sh`，在 50 MHz 下只发送一个载荷字节，观察真实超时、NAK、重新就绪和同一会话中的完整重传。异常断流后如未收到重新就绪字符，建议复位重试。失败时 SRAM 可能有部分数据，ROM 不跳转。CRC 仅检测传输损坏，允许接触下载口的人运行任意程序，请在可信实验环境中控制绑带与串口访问。

## 构建、验证与交付

从仓库根目录执行，工具要求见 [MPC 说明](../mpc/README.md)。

```bash
boot/build.sh
mpc/prepare.sh
mpc/check.sh
boot/test/check.sh
boot/test/isolation.sh
python3 boot/test/host.py
# 执行 mpc/gate.sh 100 后，用相同工作目录检查 ROM 的首个串口字符
boot/test/gate.sh "$work/fixed"
```

- `boot/build.sh` 使用 GNU RISC-V binutils 生成 `Peripheral/spinal/target/boot/isp.bin`、`ics55_ecos_rom_1024x32_m8_b1.romcode` 与离线功能模型 `rom.v`。每行是一个 32 位二进制字，按小端从镜像取字，共 1024 行，不足处补零。原始下载包保持不变。
- 官方包的 `.romcode` 为全零。**流片前必须按工厂流程提交并确认个性化 ROM 内容**，核对最终文件哈希和宏视图。仿真模型和综合所用 Liberty/LEF 不会把程序写入硅片。Frame 导入还需匹配当前 ROM 模型哈希。
- 独立 ROM 测试比对原厂 `.v`、`_core.v` 和离线模型的全部 1024 字。Flash 模式分别使用零 ROM 和无驱动桩，运行中翻转 BOOT0。ISP 测试不提供 Flash 模型，检查无 Flash 读请求、非法长度、坏 CRC 重试、正确镜像、运行时翻转绑带、独立 ROM 地址和 SRAM 发回 `K`。伪串口测试使用 20 KiB 数据，不等同实板满容量验证。门级测试仅检查 ISP 就绪字符，完整下载由 RTL 覆盖。
