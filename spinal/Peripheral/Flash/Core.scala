package CPU_TEST.peripheral.Flash

import CPU_TEST.peripheral.Common.QspiMaster
import spinal.core._

trait FlashCoreApi {
  /** Bus -> Core 组合读请求；当前请求须保持到上层接受响应。
    * @param addr 相对 FLASH_BASE 的字节地址
    * @param size AXI size 编码：0=1 Byte，1=2 Byte，2=4 Byte
    */
  def cr_read_req(addr: UInt, size: UInt, ready: Bool = True): Unit

  /** Core -> Bus：当前读请求的数据已就绪（缓存命中或 Driver 返回数据）。 */
  def cr_read_ready(): Bool

  /** Core -> Bus：32 位对齐读数据。 */
  def cr_read_data(): Bits

  // 写/擦除接口：仅 cfg.withEraseWrite=true 时产生实际逻辑。
  def cr_write_req(addr: UInt): Unit
  def cr_write_data(data: Bits): Unit
  def cr_write_ready(): Bool
  def cr_write_active(): Bool
  def cr_erase_req(addr: UInt): Unit

  /** Driver 已处于可接收命令的 ready 状态（Bus 写路径用，不暴露 Driver FSM）。 */
  def cr_cmd_ready(): Bool
}

/** Flash 读缓存/预取与 Driver 管理层（Area）。
  *
  * 读命中路径完全组合直通：地址比较、数据选择均在同一个周期内完成，
  * 不增加 Bus/Driver 之间的额外等待周期。
  */
case class FlashCore(Qspi: QspiMaster, cfg: FlashCfg = FlashCfg()) extends Area with FlashCoreApi {
  private val driver = new FlashDriver(Qspi, cfg)

  // Bus -> Core 组合读请求输入；默认无请求。
  private val reqValid = Bool()
  private val reqAddr = UInt(24 bits)
  private val reqSize = UInt(3 bits)
  private val rspReady = Bool()
  reqValid := False
  reqAddr := 0
  reqSize := 0
  rspReady := False
  override def cr_read_req(addr: UInt, size: UInt, ready: Bool): Unit = {
    rspReady := ready
    reqValid := True
    reqAddr := addr.resized
    reqSize := size.resized
  }

  private val reqWordTag = reqAddr(23 downto 2)

  // 只判断访问是否落在当前缓存字内，不需要先把 size 转成字节数再做加法。
  private val fitsWord = (reqSize === 0) ||
    Mux(reqSize === 1, reqAddr(1 downto 0) =/= 3, reqAddr(1 downto 0) === 0)

  // AXI 保持当前读拍。地址真正交给 PHY 后，直到首字返回都不再请求换帧。
  private val reading = Reg(Bool()) init False
  private val held = Reg(Bool()) init False
  private val cacheWord = Reg(Bits(32 bits)) init 0
  private val cacheTag = Reg(UInt(22 bits)) init 0
  private val lookup = reqValid && !held
  // 只有当前读帧的首字已返回时，缓存和该帧的顺序预取才有效。
  // 换帧、写入和擦除都会退出数据阶段，无需另存 cacheValid。
  private val cached = driver.dr_read_active() && !reading && fitsWord
  private val hit = lookup && cached && reqWordTag === cacheTag
  private val next = cached && !cacheTag.andR && reqWordTag === cacheTag + 1
  private val take = lookup && (reading || next) && driver.dr_read_valid()
  private val result = Bits(32 bits)
  result := cacheWord

  when(lookup && !reading && !hit && !next) {
    driver.dr_read_req((reqWordTag ## B"00").asUInt)
  }
  when(driver.dr_read_accepted()) { reading := True }
  when(take) {
    result := driver.dr_read_data()
    cacheWord := result
    cacheTag := reqWordTag
    reading := False
  }
  // R 被阻塞时只消费一次，后续用同一份缓存值保持响应，即使读帧已结束。
  held := (held || hit || take) && !rspReady
  override def cr_read_ready(): Bool = reqValid && (held || hit || take)
  override def cr_read_data(): Bits = result

  override def cr_write_req(addr: UInt): Unit = {
    if (cfg.withEraseWrite) {
      when(driver.dr_init_done()) { driver.dr_write_req(addr) }
    }
  }
  override def cr_write_data(data: Bits): Unit = {
    if (cfg.withEraseWrite) {
      driver.dr_write_data(data)
    }
  }
  override def cr_write_ready(): Bool = {
    if (cfg.withEraseWrite) driver.dr_write_ready() else False
  }
  override def cr_write_active(): Bool = driver.dr_write_active()
  override def cr_erase_req(addr: UInt): Unit = {
    if (cfg.withEraseWrite) {
      driver.dr_erase_req(addr)
    }
  }
  override def cr_cmd_ready(): Bool = driver.dr_cmd_ready()
}
