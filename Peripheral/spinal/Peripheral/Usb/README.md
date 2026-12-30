# USB FS 数字事务控制器

固定基址 `0x40032000`，32 位对齐访问。CPU 建议使用 lw/sw。复位后禁用，寄存器清零，缓冲内容未定义。

|偏移|名称|定义|
|---|---|---|
|00|CTRL RW|bit0 EN，1 HOST（0 设备），2 IRQ_EN，3 STALL（设备），4 强制 NAK（设备）。写 0 停止并清事件、武装及 toggle|
|04|TARGET RW|[6:0] 设备地址，[11:8] 端点，主从同格式|
|08|TXLEN RW|[6:0] 发送长度 0..64，允许零长|
|0c|CMD WO|写 1 OUT、2 IN、3 SETUP。主机立即发起，设备写 1 武装一次 OUT 接收、写 2 武装一次 IN 发送。匹配的 EP0 SETUP 无需武装自动接收，固定 8 字节|
|10|STATUS RO|bit0 BUSY，1 OUT_ARM，2 IN_ARM，3 OUT 下次 DATA1，4 IN 下次 DATA1，[14:8] 最近成功接收长度，[17:16] 最近匹配命令（1/2/3）|
|14|EVENT RW1C|bit0 DONE（ACK 成功），1 NAK，2 STALL，3 CRC 错，4 PID/格式错，5 RXERROR，6 超时，7 总线复位，8 重复 DATA 已 ACK 未提交，9 非法命令，10 SETUP 成功。IRQ_EN 且任一事件置位则 irq 高|
|18|TIMEOUT RW|[23:0] 等待包或字节进展的系统周期数，0 用默认 65535|
|1c|TOGGLE RW|bit0 OUT，1 IN；软件可初始化或恢复各端点状态|
|40..7c|TX RW|16 个小端字，第一个字最低字节先发|
|80..bc|RX RO|16 个小端字，仅最近成功接收长度以内有效|

主机例程可写 CTRL=3、TARGET、TX、TXLEN，向 EVENT 写 0x7ff 清旧事件，再写 CMD=1。轮询 EVENT 非零，检查 DONE。没有对端时 OUT/SETUP 发完或 IN token 发完后超时，预期 EVENT=0x40。设备 CTRL=1，空闲时写 CMD=1 等 OUT，或准备 TX 后写 CMD=2 等 IN。武装期间 BUSY 仍可为 0。仅空闲且无待发数据时重配，切换角色先禁用。SETUP 成功后双向置 DATA1，正常成功只翻转对应方向。总线复位取消事务并清设备地址、端点、武装和 toggle。

接口为同系统时钟的包字节流，txValid && txReady 传送一字节，连续 txValid 表示一包。rxActive 覆盖整包，rxValid 标记有效字节，rxError 标记接收错误，包间须拉低 rxActive。外部 PHY/适配器负责 CDC、FS 12 Mbps、SYNC、NRZI、位填充、EOP、线状态、收发切换及包间时序、复位检测与驱动。软件负责枚举、描述符、控制传输各阶段、地址生效时机、重试及端点调度。单地址单端点上下文，无 SOF 调度、等时传输、集线器或完整协议栈。

## 使用约束

- AXI AW/W 可分开到达，支持 WSTRB。BUSY 时除清 EVENT 和禁用外，写操作忽略并报非法命令。空闲时未定义地址或写只读寄存器返回 SLVERR。软件先配置 TX、长度和地址，再武装。设备 IN 待 ACK 或等待重试期间必须保留发送内容，OUT 成功后应先读完 RX 再武装。EP0 SETUP 可抢占待处理请求。
- 主机 OUT/SETUP 的 token 和 DATA 间 `txValid` 低一个系统周期。适配器须通过 `txReady` 控制实际发送间隔。`TIMEOUT` 对停滞发送也有效，超时会中止当前包，须大于 PHY 最长正常背压和字节间隔。接收端在 `rxActive` 下降时结算，`rxError` 在包内任意周期有效。外部 `busReset` 高有效，取消事务，保留 CTRL，启用状态下用复位事件替换旧事件。
- 非法写地址始终返回 SLVERR，忙时写入合法配置地址则按命令错误处理。EP0 的新 SETUP 可抢占原控制传输上下文，接收完成会替换未读的上一包，软件应及时消费数据并重建控制传输状态。
- 接收数据直到 ACK 交付才切换可读缓冲。重复 DATA 仍回 ACK，保留上次 RX、长度、武装和 toggle。若主机收到重复 IN，软件按 bit8 重试。超时和坏包不推进 toggle。默认超时 65535 个周期仅用于联调，实际响应窗口和帧时间由系统集成者结合 PHY 约束配置。

## 独立回归

从项目根执行 `Peripheral/spinal/Peripheral/Usb/test/check.sh`。优先使用调用者的 PATH、LIBERTY 和 FAST_LIBERTY，缺省从项目根加载 `Peripheral/spinal/target/atim-tools/pr-env`。所有模块输出均在 `test/target/`。50、80、100 MHz 分别生成 RTL 并运行双实例与字节注入测试。100 MHz 用 ICS55 9T SVT 映射并运行同一测试，逻辑模型来自 Liberty，无 SDF。

OpenSTA 采用理想 10 ns 时钟、1 ns 输入延迟（包括系统复位同步释放）、输出最大延迟 1 ns、最小延迟 −0.1 ns、0.02 pF 负载、建立/保持不确定度 0.25/0.05 ns。分别检查慢角建立和快角保持。结果限于布局前模块级预算，布线、时钟树、复位同步器和 PHY 时序需另行签核。
