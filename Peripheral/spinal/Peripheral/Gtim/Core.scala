package CPU_TEST.peripheral.Gtim

import CPU_TEST.peripheral.Common.{Dio, TimerCascade}
import spinal.core._

case class GtimConfig(withInputFilter: Boolean = true, withSlaveModes: Boolean = true,
                      withEncoder: Boolean = true, withDmar: Boolean = true,
                      registerPwmCompare: Boolean = false)

trait GtimCoreApi {
  def cr_cr1(data: Bits, write: Bool): Bits
  def cr_cr2(data: Bits, write: Bool): Bits
  def cr_smcr(data: Bits, write: Bool): Bits
  def cr_dier(data: Bits, write: Bool): Bits
  def cr_sr(data: Bits, write: Bool): Bits
  def cr_egr(data: Bits, write: Bool): Bits
  def cr_ccmr(index: Int)(data: Bits, write: Bool): Bits
  def cr_ccer(data: Bits, write: Bool): Bits
  def cr_cnt(data: Bits, write: Bool): Bits
  def cr_psc(data: Bits, write: Bool): Bits
  def cr_arr(data: Bits, write: Bool): Bits
  def cr_rcr(data: Bits, write: Bool): Bits
  def cr_ccr(index: Int)(data: Bits, write: Bool): Bits
  def cr_dcr(data: Bits, write: Bool): Bits
  def cr_ccr_taken(index: Int, taken: Bool): Unit
  def cr_dmar_word(advance: Bool): UInt
  def cr_irq(): Bool
  def cr_trgo(): Bool
  def cr_dma_update(): Bool
  def cr_dma_capture(): Bits
  def cr_dma_trigger(): Bool
}

/** Core 持有配置及生效值，Driver 只读取配置并返回实时事件。 */
case class GtimControl() extends Area {
  val cr1 = Reg(Bits(10 bits)) init 0
  val cr2 = Reg(Bits(8 bits)) init 0
  val smcr = Reg(Bits(16 bits)) init 0
  val ccmr = Vec(Reg(Bits(16 bits)) init 0, 2)
  val ccer = Reg(Bits(16 bits)) init 0
  val egr = Bits(7 bits)
  val rcr = Reg(UInt(8 bits)) init 0
  val arr = Reg(UInt(32 bits)) init U(0xffffffffL, 32 bits)
  val arrActive = Reg(UInt(32 bits)) init U(0xffffffffL, 32 bits)
  val pscActive = Reg(UInt(16 bits)) init 0
  val ccrActive = Vec(Reg(UInt(32 bits)) init 0, 4)
  def channel(i: Int): Bits = ccmr(i / 2)((i % 2) * 8, 8 bits)
  def select(i: Int): UInt = channel(i)(1 downto 0).asUInt
}

case class GtimCore(dio: Dio, etr: Bool, itr: Bits, cfg: GtimConfig = GtimConfig(),
                    cascade: Option[TimerCascade] = None) extends Area with GtimCoreApi {
  private val control = GtimControl()
  import control._
  private val driver = GtimDriver(dio, etr, itr, control, cfg, cascade)
  private val dier = Reg(Bits(15 bits)) init 0
  private val sr = Reg(Bits(13 bits)) init 0
  private val psc = Reg(UInt(16 bits)) init 0
  private val ccr = Vec(Reg(UInt(32 bits)) init 0, 4)
  private val dcr = cfg.withDmar generate (Reg(Bits(13 bits)) init 0)
  private val dmaIndex = cfg.withDmar generate (Reg(UInt(5 bits)) init 0)
  private val update = driver.dr_update()
  private val request = driver.dr_update_request()
  private val trigger = driver.dr_trigger()
  private val events = driver.dr_cc_events()
  private val captures = driver.dr_captures()

  when(update) { pscActive := psc }
  when(!cr1(7) || update) { arrActive := arr }
  for (i <- 0 until 4) {
    when(captures(i)) { ccr(i) := driver.dr_capture_data(i) }
    when(select(i) === 0 && (!channel(i)(3) || update)) { ccrActive(i) := ccr(i) }
  }

  // 写 0 清与 CCR 读清可同时发生；同拍硬件事件优先。CCxOF 只能由 SR 清除。
  private val clear = Bits(13 bits)
  private val taken = Bits(4 bits)
  // 同拍读已快照旧 CCR，新值和 CCxIF 留给下一次读，不算覆盖。
  val over = captures & sr(4 downto 1) & ~taken
  private val set = over ## B"00" ## trigger ## False ## events ## request
  sr := (sr & ~clear & ~(taken.resize(13) |<< 1)) | set

  override def cr_cr1(data: Bits, write: Bool): Bits = {
    when(write) {
      cr1 := data.resized
      when(driver.dr_dir_auto()) { cr1(4) := cr1(4) }
    }
    // A simultaneous configuration write cannot restart a completed one-shot.
    when(cr1(3) && update) { cr1(0) := False }
      .elsewhen(driver.dr_start() && !cr1(0)) { cr1(0) := True }
    when(driver.dr_dir_change()) { cr1(4) := driver.dr_direction() }
    cr1
  }
  private def config(reg: Bits, mask: Int, data: Bits, write: Bool): Bits = {
    when(write) { reg := data.resize(reg.getWidth) & B(mask, reg.getWidth bits) }
    reg
  }
  override def cr_cr2(data: Bits, write: Bool): Bits = config(cr2, 0xf8, data, write)
  override def cr_smcr(data: Bits, write: Bool): Bits = config(smcr, 0xfff7, data, write)
  override def cr_dier(data: Bits, write: Bool): Bits = config(dier, 0x5f5f, data, write)
  override def cr_ccer(data: Bits, write: Bool): Bits = config(ccer, 0xbbbb, data, write)
  override def cr_sr(data: Bits, write: Bool): Bits = {
    clear := Mux(write, ~data.resize(13), B(0, 13 bits))
    sr
  }
  override def cr_egr(data: Bits, write: Bool): Bits = {
    egr := Mux(write, data.resize(7) & B(0x5f, 7 bits), B(0, 7 bits))
    B(0, 7 bits)
  }
  override def cr_ccmr(index: Int)(data: Bits, write: Bool): Bits = {
    val reg = ccmr(index)
    when(write) {
      reg := data.resized
      for (j <- 0 until 2) {
        when(ccer((index * 2 + j) * 4)) { reg(j * 8, 2 bits) := reg(j * 8, 2 bits) }
      }
    }
    reg
  }
  override def cr_cnt(data: Bits, write: Bool): Bits = driver.dr_cnt(data, write)
  override def cr_psc(data: Bits, write: Bool): Bits = {
    when(write) { psc := data.asUInt.resized }
    psc.asBits
  }
  override def cr_arr(data: Bits, write: Bool): Bits = {
    when(write) {
      arr := data.asUInt
      when(!cr1(7)) { arrActive := data.asUInt }
    }
    arr.asBits
  }
  override def cr_rcr(data: Bits, write: Bool): Bits = {
    when(write) { rcr := data.asUInt.resized }
    rcr.asBits
  }
  override def cr_ccr(index: Int)(data: Bits, write: Bool): Bits = {
    when(write && select(index) === 0) {
      ccr(index) := data.asUInt
      when(!channel(index)(3)) { ccrActive(index) := data.asUInt }
    }
    ccr(index).asBits
  }
  override def cr_ccr_taken(index: Int, read: Bool): Unit = taken(index) := read && select(index) =/= 0

  override def cr_dcr(data: Bits, write: Bool): Bits = {
    if (!cfg.withDmar) B(0, 13 bits) else {
      when(write) { dmaIndex := 0 }
      config(dcr, 0x1f1f, data, write)
    }
  }
  // DMAR 是间接地址而非数据寄存器，读写共用一个自动回绕索引。
  override def cr_dmar_word(advance: Bool): UInt = {
    if (!cfg.withDmar) U(0, 6 bits) else {
      val first = dcr(4 downto 0).asUInt
      val last = dcr(12 downto 8).asUInt
      val legal = (first +^ last) <= 16 // CR1 through CCR4, never DCR or DMAR
      when(legal && advance) { dmaIndex := Mux(dmaIndex >= last, U(0), dmaIndex + 1) }
      Mux(legal, first +^ dmaIndex, U(63,6 bits))
    }
  }
  override def cr_irq(): Bool = (sr(6 downto 0) & dier(6 downto 0)).orR
  override def cr_trgo(): Bool = driver.dr_trgo()
  override def cr_dma_update(): Bool = RegNext(request && dier(8)) init False
  override def cr_dma_trigger(): Bool = RegNext(trigger && dier(14)) init False
  override def cr_dma_capture(): Bits = {
    val source = Mux(cr2(3), B(4 bits, default -> update), events)
    RegNext(source & dier(12 downto 9)) init 0
  }
}
