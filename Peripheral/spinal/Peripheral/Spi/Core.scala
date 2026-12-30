package CPU_TEST.peripheral.Spi

import spinal.core._
import spinal.lib._

trait SpiCoreApi {
  def cr_ctrl(data: Bits, write: Bool): Bits
  def cr_clkdiv(data: Bits, write: Bool): Bits
  def cr_data(data: Bits, write: Bool): Bits
  def cr_status(data: Bits, write: Bool): Bits
  def cr_irq_en(data: Bits, write: Bool): Bits
  def cr_irq_pending(data: Bits, write: Bool): Bits
  def cr_data_ready(): Bool
  def cr_data_valid(): Bool
  def cr_data_pop(): Unit
  def cr_mode_change(): Bool
  def cr_irq(): Bool
}

case class SpiCore(spi: SpiPins, withInterrupt: Boolean = true) extends Area with SpiCoreApi {
  private val ctrl = Reg(Bits(32 bits)) init 0
  private val div = Reg(Bits(8 bits)) init 0
  private val slaveMode = ctrl(2)
  private val raw = ctrl(15 downto 8).asUInt
  private val length = Mux(raw === 0, U(8, 6 bits), Mux(raw > 32, U(32, 6 bits), raw.resize(6)))
  private val timing = Reg(Bits(16 bits)) init 0
  private val timeout = Reg(Bits(16 bits)) init 0
  private val queued = ctrl(7) && !slaveMode
  private val tx = StreamFifo(Bits(32 bits),4,latency=1)
  private val aborting = Bool().allowOverride
  aborting := False
  private val driver = SpiDriver(spi,slaveMode,ctrl(0),ctrl(1),length,div.asUInt,
    ctrl(4),ctrl(3),ctrl(5),ctrl(6),timing,ctrl(17 downto 16).asUInt,queued && ctrl(18) && tx.io.pop.valid,ctrl(19),ctrl(20))
  driver.crcEnable := ctrl(21)
  val checksums = driver.checksums
  def clearCrc(data: Bits,write: Bool): Unit = driver.crcClear := (write && data(0) && !busy)
  private val busy = driver.dr_busy() || tx.io.occupancy =/= 0
  private val age = Reg(UInt(16 bits)) init 0
  private val expired = slaveMode && busy && timeout.orR && age === timeout.asUInt-1
  when(!slaveMode || !busy || driver.dr_done()) { age := 0 }
    .elsewhen(!age.andR) { age := age+1 }
  def cr_timing(data: Bits,write: Bool): Bits = { when(write && !busy) { timing := data.resized }; timing }
  def cr_timeout(data: Bits,write: Bool): Bits = { when(write && !busy) { timeout := data.resized }; timeout }
  def ctrlBlocked: Bool = !slaveMode && busy
  private val modeChange = Bool(); modeChange := False
  override def cr_mode_change(): Bool = modeChange
  override def cr_ctrl(data: Bits, write: Bool): Bits = {
    // 主机忙时总线等待。从机被选中时忽略 CTRL 写，避免外部主机卡死 MMIO。
    when(write && !busy) {
      ctrl := data & B(0x3fffff,32 bits)
      modeChange := data(2) =/= slaveMode || data(7) =/= ctrl(7)
    }
    ctrl
  }
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write) { div := data(7 downto 0) }
    div
  }

  private val done = driver.dr_done()
  private val masterRx = Reg(Bits(32 bits)) init 0
  when(modeChange) { masterRx := 0 } elsewhen(done && !slaveMode && !queued) { masterRx := driver.dr_data() }

  // 从机不能反压 SCK。保留已入队的字，FIFO 满时丢弃新字并置 OVERRUN。
  private val rx = StreamFifo(Bits(32 bits), 4, latency = 1)
  val levels = tx.io.availability.asBits ## False ## rx.io.occupancy.asBits
  private val received = (slaveMode || queued) && done && !aborting && !(ctrl(19) && ctrl(20))
  private val overflow = received && !rx.io.push.ready
  rx.io.flush := modeChange || (queued && aborting)
  tx.io.flush := modeChange || aborting
  tx.io.pop.ready := queued && !driver.dr_busy() && !aborting
  when(tx.io.pop.fire) { driver.dr_write(tx.io.pop.payload) }
  rx.io.push.valid := received && rx.io.push.ready
  rx.io.push.payload := driver.dr_data()
  rx.io.pop.ready := False
  override def cr_data_ready(): Bool = slaveMode || Mux(queued,tx.io.push.ready,!busy)
  // Master DMA readiness is consumed by a DATA read, independently of the W1C IRQ flag.
  private val unread = RegInit(False)
  private val taken = False
  when(modeChange || taken) { unread := False }
  when(done && !slaveMode && !queued && !modeChange && !(ctrl(19) && ctrl(20))) { unread := True }
  // An aborted DMA write may reach DATA after EN clears. Invalidate only DMA readiness:
  // the master still clocks the frame to completion and updates DATA and the W1C events.
  def abortDma(abort: Bool): Unit = {
    val discard = RegInit(False)
    aborting := abort || discard
    when(!driver.dr_busy() || done) { discard := False }
    when(abort && !slaveMode && !done) { discard := True }
    when(!slaveMode && (abort || (discard && done))) { unread := False }
  }
  def clockBusy: Bool = busy
  def dmaTx: Bool = !slaveMode && cr_data_ready()
  override def cr_data_valid(): Bool = Mux(slaveMode || queued, rx.io.pop.valid, unread)
  override def cr_data_pop(): Unit = {
    rx.io.pop.ready := slaveMode || queued
    taken := !slaveMode && !queued
  }
  override def cr_data(data: Bits, write: Bool): Bits = {
    tx.io.push.valid := write && queued && !aborting
    tx.io.push.payload := data
    when(write && !queued) { driver.dr_write(data) }
    Mux(slaveMode || queued, Mux(rx.io.pop.valid, rx.io.pop.payload, B(0, 32 bits)), masterRx)
  }

  private def eventBits(data: Bits): Bits = data(6 downto 4) ## data(2 downto 1)
  private val clear = Bits(5 bits); clear := 0
  private val flags = Reg(Bits(5 bits)) init 0
  private val events = expired ## overflow ## driver.dr_frame_error() ## (done && !slaveMode && !queued && !(ctrl(19) && ctrl(20))) ## done
  flags := Mux(modeChange, B(0, 5 bits), (flags & ~clear) | events)
  // 主机 RX_VALID 是 W1C 事件；从机 RX_VALID 始终反映 FIFO 非空。
  private val sources = flags(4 downto 2) ## False ## Mux(slaveMode || queued, rx.io.pop.valid, flags(1)) ## flags(0)
  override def cr_status(data: Bits, write: Bool): Bits = {
    when(write) { clear := eventBits(data) }
    sources ## busy
  }

  private val irqEn = if (withInterrupt) Reg(Bits(7 bits)) init 0 else B(0, 7 bits)
  private val pending = if (withInterrupt) sources ## False else B(0, 7 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { irqEn := data(6 downto 0) & B"1110110" }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { clear := eventBits(data) }
    pending
  }
  override def cr_irq(): Bool = (pending & irqEn).orR
}
