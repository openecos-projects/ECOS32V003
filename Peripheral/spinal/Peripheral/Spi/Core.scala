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
  private val driver = SpiDriver(spi, slaveMode, ctrl(0), ctrl(1), length, div.asUInt)
  private val busy = driver.dr_busy()
  private val modeChange = Bool(); modeChange := False
  override def cr_mode_change(): Bool = modeChange
  override def cr_ctrl(data: Bits, write: Bool): Bits = {
    // 主机忙时总线等待。从机被选中时忽略 CTRL 写，避免外部主机卡死 MMIO。
    when(write && !busy) {
      ctrl := data & B(0xffffffe7L, 32 bits)
      modeChange := data(2) =/= slaveMode
    }
    ctrl
  }
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write) { div := data(7 downto 0) }
    div
  }

  private val done = driver.dr_done()
  private val masterRx = Reg(Bits(32 bits)) init 0
  when(modeChange) { masterRx := 0 } elsewhen(done && !slaveMode) { masterRx := driver.dr_data() }

  // 从机不能反压 SCK。保留已入队的字，FIFO 满时丢弃新字并置 OVERRUN。
  private val rx = StreamFifo(Bits(32 bits), 4, latency = 1)
  private val received = slaveMode && done
  private val overflow = received && !rx.io.push.ready
  rx.io.flush := modeChange
  rx.io.push.valid := received && rx.io.push.ready
  rx.io.push.payload := driver.dr_data()
  rx.io.pop.ready := False
  override def cr_data_ready(): Bool = slaveMode || !busy
  // Master DMA readiness is consumed by a DATA read, independently of the W1C IRQ flag.
  private val unread = RegInit(False)
  private val taken = False
  when(modeChange || taken) { unread := False }
  when(done && !slaveMode && !modeChange) { unread := True }
  // An aborted DMA write may reach DATA after EN clears. Invalidate only DMA readiness:
  // the master still clocks the frame to completion and updates DATA and the W1C events.
  def abortDma(abort: Bool): Unit = {
    val discard = RegInit(False)
    when(!busy || done) { discard := False }
    when(abort && !slaveMode && !done) { discard := True }
    when(!slaveMode && (abort || (discard && done))) { unread := False }
  }
  def clockBusy: Bool = busy
  def dmaTx: Bool = !slaveMode && !busy
  override def cr_data_valid(): Bool = Mux(slaveMode, rx.io.pop.valid, unread)
  override def cr_data_pop(): Unit = {
    rx.io.pop.ready := slaveMode
    taken := !slaveMode
  }
  override def cr_data(data: Bits, write: Bool): Bits = {
    when(write) { driver.dr_write(data) }
    Mux(slaveMode, Mux(rx.io.pop.valid, rx.io.pop.payload, B(0, 32 bits)), masterRx)
  }

  // 事件只存 bit5、4、2、1；STATUS 和中断寄存器的 bit3 保留读零。
  private def eventBits(data: Bits): Bits = data(5 downto 4) ## data(2 downto 1)
  private val clear = Bits(4 bits); clear := 0
  private val flags = Reg(Bits(4 bits)) init 0
  private val events = overflow ## driver.dr_frame_error() ## (done && !slaveMode) ## done
  flags := Mux(modeChange, B(0, 4 bits), (flags & ~clear) | events)
  // 主机 RX_VALID 是 W1C 事件；从机 RX_VALID 始终反映 FIFO 非空。
  private val sources = flags(3 downto 2) ## False ## Mux(slaveMode, rx.io.pop.valid, flags(1)) ## flags(0)
  override def cr_status(data: Bits, write: Bool): Bits = {
    when(write) { clear := eventBits(data) }
    sources ## busy
  }

  private val irqEn = if (withInterrupt) Reg(Bits(6 bits)) init 0 else B(0, 6 bits)
  private val pending = if (withInterrupt) sources ## False else B(0, 6 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { irqEn := data(5 downto 0) & B"110111" }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { clear := eventBits(data) }
    pending
  }
  override def cr_irq(): Bool = (pending & irqEn).orR
}
