package CPU_TEST.peripheral.Uart

import spinal.core._
import spinal.lib._

case class UartDriverConfig(fifoDepth: Int = 8, rxIdleBitTimes: Int = 4) {
  require(fifoDepth >= 2 && isPow2(fifoDepth))
  require(rxIdleBitTimes >= 0 && rxIdleBitTimes <= 255)
}

trait UartCoreApi {
  def cr_clkdiv(data: Bits, write: Bool): Bits
  def cr_data(data: Bits, write: Bool): Bits
  def cr_status(data: Bits, write: Bool): Bits
  def cr_irq_en(data: Bits, write: Bool): Bits
  def cr_irq_pending(data: Bits, write: Bool): Bits
  def cr_version(data: Bits, write: Bool): Bits
  def cr_data_ready(): Bool
  def cr_data_valid(): Bool
  def cr_data_pop(): Unit
  def cr_irq(): Bool
}

case class UartCore(dio: AxiUartIo, cfg: UartDriverConfig = UartDriverConfig(),
                    withInterrupt: Boolean = true, compact: Boolean = false) extends Area with UartCoreApi {
  private val irqEnabled = withInterrupt && !compact
  private val driver = UartDriver(dio, if (irqEnabled) cfg.rxIdleBitTimes else 0)
  private val div = Reg(Bits(16 bits)) init 0
  driver.dr_cfg_clkdiv(div.asUInt)
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write) { div := data.resized }
    div
  }

  private val push, pop = Bool()
  push := False
  pop := False
  private val txData = Bits(8 bits); txData := 0
  private val txReady, rxValid = Bool()
  private val rxData = Bits(8 bits)
  private val status = Bits(13 bits)
  private val clear = Bits(6 bits); clear := 0
  private val pending = Bits(6 bits)

  if (compact) {
    // SoC 精简版：直接送移位器，接收槽保留最新字节。同拍出入时新字节优先。
    txReady := driver.dr_write_ready()
    when(push && txReady) { driver.dr_write_data(txData) }
    val valid = RegInit(False)
    valid := (valid && !pop) || driver.dr_read_valid()
    rxValid := valid
    rxData := RegNextWhen(driver.dr_read_data(), driver.dr_read_valid()) init 0
    status := (rxValid ## txReady).resized
    pending := 0
  } else {
    val tx = StreamFifo(Bits(8 bits), cfg.fifoDepth, latency = 1)
    val rx = StreamFifo(Bits(8 bits), cfg.fifoDepth, latency = 1)
    txReady := tx.io.push.ready
    tx.io.push.valid := push && txReady // 满写丢弃，不阻塞 MMIO
    tx.io.push.payload := txData
    tx.io.pop.ready := driver.dr_write_ready()
    when(tx.io.pop.fire) { driver.dr_write_data(tx.io.pop.payload) }
    val txIdle = driver.dr_write_ready() && tx.io.occupancy === 0

    rx.io.push.valid := driver.dr_read_valid() && rx.io.push.ready
    rx.io.push.payload := driver.dr_read_data()
    rx.io.pop.ready := pop
    rxValid := rx.io.pop.valid
    val last = RegNextWhen(rx.io.pop.payload, rx.io.pop.fire) init 0
    rxData := Mux(rxValid, rx.io.pop.payload, last)

    // W1C 只清既有事件，新的错误或空闲事件优先置位。
    val frame, over, idle = RegInit(False)
    frame := (frame && !clear(2) && !clear(4)) || driver.dr_frame_error()
    over := (over && !clear(2) && !clear(5)) || (driver.dr_read_valid() && !rx.io.push.ready)
    idle := (idle && !clear(3)) || driver.dr_rx_idle()
    val error = frame || over
    status := !txReady ## tx.io.availability.resize(4) ## rx.io.occupancy.resize(4) ##
      txReady ## error ## rxValid ## txIdle
    pending := over ## frame ## idle ## error ## txReady ## rxValid
  }

  override def cr_data(data: Bits, write: Bool): Bits = {
    when(write) { push := True; txData := data.resized }
    rxData
  }
  override def cr_data_ready(): Bool = txReady
  override def cr_data_valid(): Bool = rxValid
  override def cr_data_pop(): Unit = pop := True
  override def cr_status(data: Bits, write: Bool): Bits = status
  override def cr_version(data: Bits, write: Bool): Bits = B(0x55410100L, 32 bits)

  private val irqEn = if (irqEnabled) Reg(Bits(6 bits)) init 0 else B(0, 6 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (irqEnabled) when(write) { irqEn := data.resized }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (irqEnabled) when(write) { clear := data.resized }
    if (irqEnabled) pending else B(0, 6 bits)
  }
  override def cr_irq(): Bool = (irqEn & pending).orR
}
