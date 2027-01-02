package CPU_TEST.peripheral.I2c

import spinal.core._
import spinal.lib._

/** write 是总线写提交脉冲，返回值始终为当前读值；RXDATA 读清另由握手触发。 */
trait I2cCoreApi {
  def cr_ctrl(data: Bits, write: Bool): Bits
  def cr_clkdiv(data: Bits, write: Bool): Bits
  def cr_txdata(data: Bits, write: Bool): Bits
  def cr_cmd(data: Bits, write: Bool): Bits
  def cr_status(data: Bits, write: Bool): Bits
  def cr_rxdata(data: Bits, write: Bool): Bits
  def cr_irq_en(data: Bits, write: Bool): Bits
  def cr_irq_pending(data: Bits, write: Bool): Bits
  def cr_ownaddr(data: Bits, write: Bool): Bits
  def cr_cmd_ready(): Bool
  def cr_rxdata_hold(): Unit
  def cr_rxdata_pop(): Unit
  def cr_irq(): Bool
}

case class I2cCore(io: I2cDriverIo, cfg: I2cDriverConfig = I2cDriverConfig(), withInterrupt: Boolean = true)
    extends Area with I2cCoreApi {
  private val driver = I2cDriver(io, cfg)
  private val ev = driver.dr_events()
  private val ctrl = Reg(Bits(32 bits)) init 1
  private val clkdiv = Reg(Bits(cfg.clkDivWidth bits)) init 0
  private val ownAddr = Reg(Bits(11 bits)) init 0
  private val txData, rxData = Reg(Bits(8 bits)) init 0
  private val slave = ctrl(2)
  driver.filter := ctrl(3)
  driver.balanced := ctrl(6)
  driver.pecEnable := ctrl(5)
  val pec = driver.pec
  def clearPec(data: Bits,write: Bool): Unit = driver.pecClear := (write && data(0) && cr_cmd_ready())
  driver.tenBit := ctrl(4)
  driver.fullAddress := ownAddr(10 downto 1)
  private val remaining = Reg(UInt(16 bits)) init 0
  private val streamRead, stopping, autoStop, inFlight = RegInit(False)
  private val stream = remaining =/= 0 || stopping
  def streamStatus = (!txValid) ## stream ## streamRead ## remaining
  private val invalid = Bool(); invalid := False
  def cr_stream(data: Bits, write: Bool): Unit = {
    when(write) {
      when(ctrl(0) && !slave && !stream && !driver.dr_busy() && data(15 downto 0).orR && !data(31 downto 18).orR) {
        remaining := data(15 downto 0).asUInt
        streamRead := data(16); autoStop := data(17)
      } otherwise { invalid := True }
    }
  }
  driver.dr_cfg(ctrl(0), slave, ctrl(1), clkdiv.asUInt, ownAddr(7 downto 1), ownAddr(0))

  override def cr_ctrl(data: Bits, write: Bool): Bits = {
    when(write && (!data(0) || !clockBusy)) { ctrl := data & B(127,32 bits) }
    ctrl
  }
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write && !driver.dr_busy() && !stream) { clkdiv := data.resized }
    clkdiv
  }
  override def cr_ownaddr(data: Bits, write: Bool): Bits = {
    when(write && !driver.dr_slave_busy()) { ownAddr := data.resized }
    ownAddr
  }

  override def cr_cmd_ready(): Bool = !driver.dr_busy() && !stream
  override def cr_cmd(data: Bits, write: Bool): Bits = {
    val legal = CountOne(data(5 downto 4) ## data(2 downto 0)) === 1 && !data(7 downto 6).orR && (!data(3) || data(2))
    when(write && !legal) { invalid := True }
    when(write && legal && ctrl(0) && !slave && cr_cmd_ready()) {
      when(data(5)) { driver.recover() }
      when(data(0)) { driver.dr_start() }
      when(data(1)) { driver.dr_write_byte(txData) }
      when(data(2)) { driver.dr_read_byte(data(3)) }
      when(data(4)) { driver.dr_stop() }
    }
    B(0, 8 bits) // 只写命令，无可读状态
  }

  // 从机发送槽：空槽可同拍旁路；取旧字节与写新字节同拍时保留新字节。
  private val txValid = RegInit(False)
  private val txPush = False
  private val txIn = Bits(8 bits)
  txIn := 0
  override def cr_txdata(data: Bits, write: Bool): Bits = {
    when(write && !(stream && (streamRead || (txValid && !launchTx)))) { txPush := True; txIn := data.resized }
    txData
  }
  when(txPush) { txData := txIn }
  val launchTx = remaining =/= 0 && !streamRead && !driver.dr_busy() && txValid && !slave && ctrl(0)
  txValid := ctrl(0) && (slave || (remaining =/= 0 && !streamRead)) &&
    Mux(ev.txTaken || launchTx, txValid && txPush, txValid || txPush)

  // 旧响应尚未握手时收到新字节，即使两次数据相同，旧响应也不能清新 RX_VALID。
  private val replaced = RegInit(False)
  private val pop = False
  override def cr_rxdata(data: Bits, write: Bool): Bits = rxData
  override def cr_rxdata_hold(): Unit = when(ev.rxValid) { replaced := True }
  override def cr_rxdata_pop(): Unit = {
    pop := !replaced
    replaced := False
  }
  when(ev.rxValid) { rxData := ev.rxData }

  // STATUS 和 IRQ_PENDING 共用一组粘滞位，硬件置位优先于 W1C / 读清。
  private val clear = Bits(19 bits)
  clear := 0
  private def sticky(bit: Int, set: Bool, readClear: Bool = False): Bool = {
    val pending = RegInit(False)
    when(clear(2) || clear(bit) || readClear) { pending := False }
    when(set) { pending := True }
    pending
  }
  private val done = sticky(1, ev.done)
  private val ackError = sticky(3, ev.ackError)
  private val serviceTimeout = Bool()
  private val timeout = sticky(4, ev.timeout || serviceTimeout)
  private val rxValid = sticky(8, ev.rxValid, pop)
  private val arb = sticky(16, ev.arbitration)
  private val stuck = sticky(17, ev.stuck)
  private val invalidCmd = sticky(18, invalid)
  val serviceWait = Reg(UInt(cfg.timeoutLog2 bits)) init 0
  val starved = remaining =/= 0 && !driver.dr_busy() && Mux(streamRead,rxValid,!txValid)
  when(starved) { serviceWait := serviceWait + 1 } otherwise { serviceWait := 0 }
  val expired = starved && serviceWait.andR
  serviceTimeout := expired
  when(!ctrl(0) || slave || ev.arbitration || ev.timeout) {
    remaining := 0; stopping := False; inFlight := False
  } elsewhen(expired) {
    remaining := 0; stopping := True; inFlight := False
  } elsewhen(inFlight && ev.done) {
    inFlight := False
    when(remaining === 1 || ev.ackError) {
      remaining := 0; stopping := autoStop || ev.ackError
    } otherwise { remaining := remaining - 1 }
  } elsewhen(!driver.dr_busy()) {
    when(stopping) { driver.dr_stop(); stopping := False }
    .elsewhen(launchTx) { driver.dr_write_byte(txData); inFlight := True }
    .elsewhen(remaining =/= 0 && streamRead && !rxValid) {
      driver.dr_read_byte(remaining === 1); inFlight := True
    }
  }
  def clockBusy: Bool = stream || driver.dr_busy() || driver.dr_slave_busy() || driver.dr_stretching() || io.sclLow || io.sdaLow
  def dmaRx: Bool = ctrl(0) && rxValid
  def dmaTx: Bool = ctrl(0) && !txValid && (slave || (!streamRead && remaining > inFlight.asUInt.resize(16)))
  private val hit = sticky(10, ev.addrHit)
  private val stop = sticky(12, ev.stop)
  private val over = sticky(13, slave && ev.rxValid && rxValid && !pop && !clear(8) && !clear(2))
  private val under = sticky(14, ev.underrun)
  private val nack = sticky(15, ev.nack)
  driver.dr_slave_data(Mux(txValid, txData, txIn), txValid || txPush, rxValid)

  private val error = ackError || timeout || over || under || nack || arb || stuck || invalidCmd
  private val scl = driver.dr_scl()
  private val sda = driver.dr_sda()
  private val status = Cat(invalidCmd, stuck, arb, nack, under, over, stop, driver.dr_stretching(), hit, driver.dr_slave_busy(),
    rxValid, sda, scl, !(scl && sda), timeout, ackError, error, done, driver.dr_busy() || stream)
  override def cr_status(data: Bits, write: Bool): Bits = {
    when(write) { clear := data.resized }
    status
  }

  private val irqEn = if (withInterrupt) Reg(Bits(32 bits)) init 0 else B(0, 32 bits)
  private val pending = if (withInterrupt) status & B(0x7f51e, 19 bits) else B(0, 19 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { irqEn := data.resized }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { clear := data.resized }
    pending
  }
  override def cr_irq(): Bool = if (withInterrupt) (irqEn(18 downto 0) & pending).orR else False
}
