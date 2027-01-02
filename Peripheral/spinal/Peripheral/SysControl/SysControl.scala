package CPU_TEST.peripheral.SysControl

import CPU_TEST.SysConfig.Sys
import CPU_TEST.peripheral.PeripheralConfig
import spinal.core._
import spinal.lib._
import spinal.lib.bus.amba4.axilite.AxiLite4

/** One independent transaction per direction. Capture read data on AR, including
  * when a write commits on the same edge (the read sees the previous value). */
private[SysControl] class Registers(a: AxiLite4, base: BigInt) extends Area {
  val live = !ClockDomain.current.isResetActive
  val aw, w, b, r, writeError, readError = RegInit(False)
  val address = Reg(UInt(32 bits))
  val data, result = Reg(Bits(32 bits))
  val mask = Reg(Bits(4 bits))
  a.aw.ready := live && !aw && !b
  a.w.ready := live && !w && !b
  when(a.aw.fire) { aw := True; address := a.aw.addr }
  when(a.w.fire) { w := True; data := a.w.data; mask := a.w.strb }
  a.b.valid := b
  a.b.resp := writeError ## False
  when(a.b.fire) { b := False }
  val commit = aw && w
  when(commit) { aw := False; w := False; b := True; writeError := True }
  def write(offset: Int, legal: Bool)(action: => Unit): Unit = {
    when(commit && address === base + offset) {
      when(!mask.orR) { writeError := False }
      when(mask.andR && legal) { writeError := False; action }
    }
  }
  a.ar.ready := live && !r
  a.r.valid := r
  a.r.data := result
  a.r.resp := readError ## False
  when(a.r.fire) { r := False }
  when(a.ar.fire) { r := True; result := 0; readError := True }
  def read(offset: Int, value: Bits): Unit = {
    when(a.ar.fire && a.ar.addr === base + offset) {
      result := value.resize(32); readError := False
    }
  }
}

case class AxiLite4SysTick() extends Component {
  noIoPrefix()
  val io = new Bundle {
    val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg))
    val irq = out Bool()
  }
  val bus = new Registers(io.axi, 0x40007000L)
  val enable, interrupt, periodic, pending = RegInit(False)
  val reload, count = Reg(UInt(32 bits)) init 0
  io.irq := pending && interrupt
  bus.read(0, periodic ## interrupt ## enable)
  bus.read(4, reload.asBits)
  bus.read(8, count.asBits)
  bus.read(12, pending.asBits)
  bus.read(16, B(ClockDomain.current.frequency.getValue.toLong, 32 bits))
  bus.write(4, True) { reload := bus.data.asUInt }
  bus.write(12, bus.data(31 downto 1) === 0) {
    when(bus.data(0)) { pending := False }
  }
  // Timeout wins over W1C. A control update takes effect at this edge, so
  // disabling suppresses the tick and a rising enable starts a fresh period.
  val control = Bool()
  control := False
  bus.write(0, bus.data(31 downto 3) === 0) {
    control := True
    enable := bus.data(0)
    interrupt := bus.data(1)
    periodic := bus.data(2)
    when(!enable && bus.data(0)) { count := reload }
  }
  when(enable && (!control || bus.data(0))) {
    when(count === 0) {
      pending := True
      when(Mux(control, bus.data(2), periodic)) { count := reload }
        .otherwise { enable := False }
    } otherwise { count := count - 1 }
  }
}

case class AxiLite4SysInfo(uidValid: Boolean = false, uid: BigInt = 0,
                           buildVersion: BigInt = 0x000a0000L,
                           externalLsi: Boolean = false, withFrontends: Boolean = false) extends Component {
  require(uid >= 0 && uid.bitLength <= 96)
  require(buildVersion >= 0 && buildVersion.bitLength <= 32)
  noIoPrefix()
  val io = new Bundle { val axi = slave(AxiLite4(PeripheralConfig.Axi4LiteCfg)) }
  val bus = new Registers(io.axi, 0x40017000L)
  def word(offset: Int, value: BigInt): Unit = bus.read(offset, B(value, 32 bits))
  word(0, 0x534f4345L) // ECOS32V003, little endian
  word(4, 0x30563233L)
  word(8, 0x3330)
  word(12, buildVersion)
  word(16, ClockDomain.current.frequency.getValue.toLong)
  word(20, 0x40001101L) // Match the cacheless Darch core's RV32IMA misa CSR.
  word(24, (4 << 16) | 20)
  word(28, 0x03010328) // USART, ATIM, GTIM, GPIO
  word(32, 0x10080202) // EXTI, DMA, I2C, SPI
  word(36, 1 | (if (externalLsi) 2 else 0) | (if (uidValid) 4 else 0))
  // RTC, BKP, PWR present. No always-on power rail, PVD or CPU stop handshake.
  word(52, if (withFrontends) 0x3f else 7)
  word(56, if (externalLsi) 40000 else 32768)
  for (i <- 0 until 3) word(40 + i * 4, if (uidValid) (uid >> (32 * i)) & 0xffffffffL else BigInt(0))
}

object SysControlGen extends App {
  for (mhz <- Seq(50, 80, 100)) {
    val cfg = Sys.spinalConfig.copy(defaultClockDomainFrequency = FixedFrequency(mhz MHz),
      targetDirectory = s"Peripheral/SysControl/test/out/$mhz")
    cfg.generateVerilog(AxiLite4SysTick())
    cfg.generateVerilog(AxiLite4SysInfo())
    cfg.generateVerilog(AxiLite4SysInfo(true, BigInt("fedcba987654321001234567", 16),
      0x89abcdefL, externalLsi = true).setDefinitionName("PersonalSysInfo"))
  }
}
