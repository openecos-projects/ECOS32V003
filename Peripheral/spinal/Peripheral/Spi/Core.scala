package CPU_TEST.peripheral.Spi

import CPU_TEST.peripheral.Common.{QspiDriver, QspiDriverCfg, QspiMaster, QspiMode}
import spinal.core._

trait SpiCoreApi {
  def cr_ctrl(data: Bits, write: Bool): Bits
  def cr_clkdiv(data: Bits, write: Bool): Bits
  def cr_data(data: Bits, write: Bool): Bits
  def cr_status(data: Bits, write: Bool): Bits
  def cr_version(data: Bits, write: Bool): Bits
  def cr_irq_en(data: Bits, write: Bool): Bits
  def cr_irq_pending(data: Bits, write: Bool): Bits
  def cr_data_ready(): Bool
  def cr_irq(): Bool
}

/** 普通四线 SPI 主机：SCK、CSN、MOSI、MISO，每个 SCK 双向各传 1 bit。 */
case class SpiCore(spi: SpiPins, timeoutCycles: Int = 100000, withInterrupt: Boolean = true)
    extends Area with SpiCoreApi {
  require(timeoutCycles >= 16)
  private val pins = QspiMaster()
  private val driver = QspiDriver(pins, QspiDriverCfg(defaultIo = M"---0", spiOnly = true))
  private val ctrl = Reg(Bits(32 bits)) init 0
  private val div = Reg(Bits(8 bits)) init 0
  private val raw = ctrl(15 downto 8).asUInt
  private val length = Mux(raw === 0, U(8, 6 bits), Mux(raw > 32, U(32, 6 bits), raw.resize(6)))

  spi.sck.o := pins.sclk.asBits
  spi.csn.o := pins.csn.asBits
  spi.mosi.o := pins.io_o(0).asBits
  for (pin <- Seq(spi.sck, spi.csn, spi.mosi)) pin.oen := 1
  spi.miso.o := 0
  spi.miso.oen := 0
  pins.io_i := B"00" ## Mux(ctrl(1), spi.mosi.o, spi.miso.i) ## False

  override def cr_ctrl(data: Bits, write: Bool): Bits = {
    when(write) {
      ctrl := data & B(0xffffffe3L, 32 bits) // 不支持 SLAVE、QUAD、QDIR
      driver.dr_io_cs(!data(0))
    }
    ctrl
  }
  override def cr_clkdiv(data: Bits, write: Bool): Bits = {
    when(write) {
      div := data(7 downto 0)
      driver.dr_cfg_div(data(7 downto 0).asUInt)
    }
    div
  }

  private val busy = RegInit(False)
  private val rx = Reg(Bits(32 bits)) init 0
  private val finish = busy && driver.dr_wr_ready() // 最后一个下降沿取走 RX
  when(finish) { busy := False }
  override def cr_data_ready(): Bool = !busy
  override def cr_data(data: Bits, write: Bool): Bits = {
    when(write) {
      busy := True
      driver.dr_wr_req(data, length, QspiMode.Spi, write = true)
    }
    rx
  }

  // 最慢 1 拍装载 + 32 个 SCK。短超时只报一次，旧帧停钟后再接受新请求。
  private val timeout = Bool(); timeout := False
  private val expired = if (timeoutCycles < 1 + 32 * 2 * 256) {
    val age = Reg(UInt(log2Up(timeoutCycles + 1) bits)) init 0
    val limit = age === timeoutCycles
    when(!busy) { age := 0 } elsewhen(!finish && !limit) {
      age := age + 1
      when(age === timeoutCycles - 1) { timeout := True }
    }
    limit
  } else False
  private val done = finish && !expired
  when(done) { rx := driver.dr_wr_rdata() }

  private val clear = Bits(3 bits); clear := 0
  private val flags = Reg(Bits(3 bits)) init 0
  flags := (flags & ~clear) | (timeout ## done ## done)
  override def cr_status(data: Bits, write: Bool): Bits = {
    when(write) { clear := data(3 downto 1) }
    flags ## busy
  }
  override def cr_version(data: Bits, write: Bool): Bits = B(0x53500400L, 32 bits)

  private val irqEn = if (withInterrupt) Reg(Bits(5 bits)) init 0 else B(0, 5 bits)
  private val pending = if (withInterrupt) False ## flags ## False else B(0, 5 bits)
  override def cr_irq_en(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { irqEn := data.resized }
    irqEn
  }
  override def cr_irq_pending(data: Bits, write: Bool): Bits = {
    if (withInterrupt) when(write) { clear := data(3 downto 1) }
    pending
  }
  override def cr_irq(): Bool = (pending & irqEn).orR
}
