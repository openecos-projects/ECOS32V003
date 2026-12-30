# TouchKey 数字控制器

固定基址 `0x40031000`，32 位对齐 AXI4-Lite，支持 WSTRB。通道位图均为 bit 0..9 对应 CH0..9。保留位读零写忽略，未定义地址及写只读寄存器返回 SLVERR。除表中注明外复位为 0。

|偏移|名称|访问|含义|
|---|---|---|---|
|00|CTRL|RW/W1P|bit0 单扫，bit1 校准扫描（优先），均写 1 触发、读零，忙时忽略。bit2 AUTO 周期使能，写 0 停止后续周期|
|04|MASK|RW|扫描通道位图，0 不启动|
|08|PERIOD|RW|低 24 位，两轮之间额外等待时钟数，复位 100000，置 AUTO 后首轮立即启动|
|0C|TIMEOUT|RW|低 16 位，start 后等待 valid 的周期上限，0 按 1，复位 1024|
|10|THRESH|RW|低 16 位按下阈值，高 16 位释放阈值，复位 0x00080010|
|14|DEBOUNCE|RW|低 8 位，连续满足条件的样本数，0 按 1，复位 1|
|18|STATUS|RO|bit0 busy，bit1 本轮校准，bits7:4 当前通道，bits25:16 已校准位图|
|1C|STATE|RO|当前按下位图|
|20|PRESS|W1C|按下事件位图|
|24|RELEASE|W1C|释放事件位图|
|28|ERROR|W1C|超时通道位图|
|2C|DONE|W1C|bit0 一轮结束（含校准或超时）|
|30|IEN|RW|bit0 按下，bit1 释放，bit2 超时，bit3 完成。任一使能事件挂起时 irq 高|
|40+4*i|RAW[i]|RO|低 16 位，最近成功采样，i=0..9|
|80+4*i|BASE[i]|RO|低 16 位，最近成功校准值，i=0..9|

按掩码从低到高扫描，启动时锁存掩码。校准成功更新 RAW 和 BASE，清该通道按下状态和去抖计数，不产生按键事件。普通扫描仅对已校准通道判断，差值 `max(RAW-BASE,0)` 达到按下阈值时按下，降至释放阈值或以下时释放。建议按下阈值大于释放阈值。超时保持原数据和按键状态，打断去抖，继续下一通道。事件独立于 IEN 锁存，置位优先于清除。

CPU 可写 MASK=1，CTRL=2，轮询 DONE bit0，检查 ERROR 和 STATUS bit16，读 RAW[0]、BASE[0]，写 DONE=1 清除，再写 CTRL=1 单扫或 CTRL=4 周期扫描。每轮前清 DONE。CTRL 的 AUTO 位按普通 RW 更新。

模拟适配器与系统时钟同步，start 为单拍，采集时锁存 channel 和 8 位 tag。仅在 start 后第 1..TIMEOUT 拍接收 valid、sample 和匹配的 responseTag，截止拍正确应答优先。每次结束或超时递增 tag，旧通道的迟到响应不更新本通道数据。适配器必须在本地复位和标签回绕前丢弃旧响应。单通道周期扫描中，若响应延迟为 L 拍，则相邻两次 start 的间距为 `L + PERIOD + 2` 拍，含一拍请求和一拍轮间调度。

## 独立验证

从仓库根目录执行 `Peripheral/spinal/Peripheral/Touch/test/check.sh`。产物在 `test/target/`。50、80、100 MHz 分档生成 RTL 并运行同一自检，100 MHz 另做 ICS55 映射、零延迟门级仿真及 SS 建立、FF 保持检查。STA 使用布局前理想时钟，约束 AXI 和同步模拟适配器端口，排除外部异步复位，不含布线寄生及复位释放检查。
