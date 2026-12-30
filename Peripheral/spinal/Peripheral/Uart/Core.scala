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
  val format = Reg(Bits(12 bits)) init 0
  val fraction = Reg(Bits(8 bits)) init 0
  val water = Reg(Bits(16 bits)) init 0x0101
  private val configIdle = Bool()
  driver.format := format(10 downto 0)
  driver.fraction := fraction.asUInt
  driver.monitorBreak := format(11)
  def requestBreak(data: Bits,write: Bool): Unit = {
    when(write && data(0) && configIdle && !driver.synchronous && driver.canSend) { driver.sendBreak() }
  }
  def cr_format(data: Bits, write: Bool): Bits = {
    when(write && configIdle && data(1 downto 0) =/= 3 && !(data(8) && data(10))) { format := data.resized }
    format
  }
  def cr_fraction(data: Bits, write: Bool): Bits = {
    when(write && configIdle) { fraction := data.resized }
    fraction
  }
  def cr_water(data: Bits, write: Bool): Bits = {
    when(write) { water := data.resized }
    water
  }
  driver.dr_cfg_clkdiv(div.asUInt)
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write) { div := data.resized }
    div
  }

  private val push, pop = Bool()
  push := False
  pop := False
  private val txData = Bits(9 bits); txData := 0
  private val txReady, rxValid = Bool()
  private val rxData = Bits(9 bits)
  private val status = Bits(16 bits)
  private val clear = Bits(11 bits); clear := 0
  private val pending = Bits(11 bits)

  if (compact) {
    format.allowUnsetRegToAvoidLatch(); fraction.allowUnsetRegToAvoidLatch(); water.allowUnsetRegToAvoidLatch()
    // SoC 精简版：直接送移位器，接收槽保留最新字节。同拍出入时新字节优先。
    driver.stopRx := False
    configIdle := False
    txReady := driver.dr_write_ready()
    when(push && txReady) { driver.dr_write_data(txData) }
    val valid = RegInit(False)
    valid := (valid && !pop) || driver.dr_read_valid()
    rxValid := valid
    rxData := RegNextWhen(driver.dr_read_data(), driver.dr_read_valid()) init 0
    status := (rxValid ## txReady).resized
    pending := 0
  } else {
    val tx = StreamFifo(Bits(9 bits), cfg.fifoDepth, latency = 1)
    val rx = StreamFifo(Bits(9 bits), cfg.fifoDepth, latency = 1)
    txReady := tx.io.push.ready
    tx.io.push.valid := push && txReady // 满写丢弃，不阻塞 MMIO
    tx.io.push.payload := txData
    tx.io.pop.ready := driver.dr_write_ready()
    when(tx.io.pop.fire) { driver.dr_write_data(tx.io.pop.payload) }
    val txIdle = !driver.transmitting && tx.io.occupancy === 0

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
    val pe, noise, txOver = RegInit(False)
    val error = frame || over || pe || txOver
    pe := (pe && !clear(2) && !clear(6)) || driver.parityError
    noise := (noise && !clear(2) && !clear(7)) || driver.noise
    txOver := (txOver && !clear(2) && !clear(8)) || (push && !txReady)
    val rxMark = rx.io.occupancy.resize(8) >= water(7 downto 0).asUInt && rxValid
    val txMark = tx.io.availability.resize(8) >= water(15 downto 8).asUInt && txReady
    driver.stopRx := rx.io.availability <= 1
    configIdle := txIdle && !driver.receiving && rx.io.occupancy === 0
    status := txOver ## noise ## pe ## !txReady ## tx.io.availability.resize(4) ## rx.io.occupancy.resize(4) ##
      txReady ## error ## rxValid ## txIdle
    val breakFlag = RegInit(False)
    breakFlag := (breakFlag && !clear(10)) || driver.breakDetected
    pending := breakFlag ## txMark ## txOver ## noise ## pe ## over ## frame ## idle ## error ## txReady ## rxMark
  }

  override def cr_data(data: Bits, write: Bool): Bits = {
    when(write) { push := True; txData := data.resized }
    rxData
  }
  override def cr_data_ready(): Bool = txReady
  override def cr_data_valid(): Bool = rxValid
  override def cr_data_pop(): Unit = pop := True
  override def cr_status(data: Bits, write: Bool): Bits = status

  def clockBusy: Bool = driver.receiving || !status(0)
  private val irqEn = if (irqEnabled) Reg(Bits(11 bits)) init 0 else B(0, 11 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (irqEnabled) when(write) { irqEn := data.resized }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (irqEnabled) when(write) { clear := data.resized }
    if (irqEnabled) pending else B(0, 11 bits)
  }
  override def cr_irq(): Bool = (irqEn & pending).orR
}
